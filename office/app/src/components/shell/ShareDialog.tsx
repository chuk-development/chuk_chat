import { CalendarClock, Check, Copy, Eye, EyeOff, KeyRound, Link2, Lock, Plus, ShieldCheck, Trash2, UserPlus, X } from 'lucide-react'
import { useEffect, useMemo, useRef, useState } from 'react'
import { toast } from 'sonner'

import { Badge } from '@/components/ui/badge'
import { Button } from '@/components/ui/button'
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { Input } from '@/components/ui/input'
import { Select, SelectContent, SelectItem, SelectSeparator, SelectTrigger, SelectValue } from '@/components/ui/select'
import { Separator } from '@/components/ui/separator'
import { Switch } from '@/components/ui/switch'
import { canWrite, keyFragment, linkOrigin, maskLink, newSlot, passwordFragment, randomId, type LinkRole, type StoredKeys } from '@/integration/crypto'
import { account3, backend, capabilities, isEmail, links3, safetyNumber, searchContacts, type Capabilities, type Contact, type ShareReadiness } from '@/integration/sharing'
import { createPasswordLink, deletePasswordLink } from '@/integration/sync'
import { formatDate, t as tNow, useT, type I18nKey, type TFn } from '@/lib/i18n'
import { cn } from '@/lib/utils'
import { me, patchDoc, setLinks, setMembers, useIndex, type DocEntry, type Member } from '@/stores/documents'
import { endOfDay, enforceLinkExpiry, isExpired, isoDay, type LinkInfo } from '@/stores/links'

import { IconButton, PersonAvatar, Tip } from './common'

const ROLE_KEY: Record<LinkRole, I18nKey> = { viewer: 'share.roleViewer', commenter: 'share.roleCommenter', editor: 'share.roleEditor' }

/** Role names in the current language (also used by the backstage). */
export function roleLabel(r: LinkRole | 'owner', t: TFn = tNow): string {
  return r === 'owner' ? t('share.owner') : t(ROLE_KEY[r])
}

const ROLES: LinkRole[] = ['viewer', 'commenter', 'editor']

function RoleSelect({ value, onChange, width = 168, label, allowRemove, onRemove, commenter }: { value: LinkRole; onChange: (r: LinkRole) => void; width?: number; label: string; allowRemove?: boolean; onRemove?: () => void; commenter: boolean }) {
  const t = useT()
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
          <SelectItem key={r} value={r} className="text-[13px]" disabled={r === 'commenter' && !commenter}>
            {roleLabel(r, t)}
            {r === 'commenter' && !commenter && <span className="ml-2 text-xs text-muted-foreground">{t('common.soon')}</span>}
          </SelectItem>
        ))}
        {allowRemove && (
          <>
            <SelectSeparator />
            <SelectItem value="__remove" className="text-[13px] text-destructive">
              {t('share.removeAccess')}
            </SelectItem>
          </>
        )}
      </SelectContent>
    </Select>
  )
}

/** A link for display: the key stays hidden ("…/d/<id>#k=••••••", "…/d/<id> · Passwort-Link"). */
export function displayLink(url: string, t: TFn = tNow): string {
  if (/#p=/.test(url)) return `${url.replace(/^https?:\/\//, '').replace(/#.*/, '')} · ${t('share.passwordLink')}`
  return maskLink(url)
}

async function copy(text: string, what = tNow('share.linkCopied')) {
  try {
    await navigator.clipboard.writeText(text)
    toast.success(what)
  } catch {
    toast.error(tNow('share.copyFailed'))
  }
}

export interface ShareDialogProps {
  docId: string | null
  open: boolean
  onOpenChange: (o: boolean) => void
  /** New keys for the document (open documents only); revokes every link. */
  onRevokeAll?: () => Promise<void>
  /** Rotate the keys and return the new ones (open documents only): single key-link revoke. */
  onRotate?: () => Promise<StoredKeys>
}

export function ShareDialog({ docId, open, onOpenChange, onRevokeAll, onRotate }: ShareDialogProps) {
  const doc = useIndex((s) => s.docs.find((d) => d.id === docId))
  return (
    <Dialog open={open && !!doc} onOpenChange={onOpenChange}>
      {doc && (
        <DialogContent onOpenAutoFocus={(e) => e.preventDefault()} className="max-h-[calc(100dvh-32px)] gap-5 overflow-y-auto rounded-xl p-6 shadow-sm sm:max-w-[560px]" data-dialog="share">
          <ShareBody doc={doc} onDone={() => onOpenChange(false)} onRevokeAll={onRevokeAll} onRotate={onRotate} />
        </DialogContent>
      )}
    </Dialog>
  )
}

/* Invite */

function InviteBox({ doc, caps, onInvite }: { doc: DocEntry; caps: Capabilities; onInvite: (people: Contact[], role: LinkRole) => Promise<void> }) {
  const t = useT()
  const [q, setQ] = useState('')
  const [picked, setPicked] = useState<Contact[]>([])
  const [results, setResults] = useState<Contact[]>([])
  const [active, setActive] = useState(0)
  const [open, setOpen] = useState(false)
  const [role, setRole] = useState<LinkRole>('editor')
  const [busy, setBusy] = useState(false)
  const inputRef = useRef<HTMLInputElement>(null)

  const exclude = useMemo(() => [doc.owner.id, ...doc.members.map((m) => m.person.id), ...picked.map((p) => p.id), ...picked.map((p) => p.email ?? '')].filter(Boolean), [doc, picked])

  useEffect(() => {
    let alive = true
    void searchContacts(q, exclude).then((r) => {
      if (!alive) return
      const typed = q.trim()
      const extra: Contact[] = isEmail(typed) && !r.some((c) => c.email?.toLowerCase() === typed.toLowerCase()) ? [{ id: `mail:${typed.toLowerCase()}`, name: typed, email: typed }] : []
      setResults([...r, ...extra].slice(0, 8))
      setActive(0)
    })
    return () => {
      alive = false
    }
  }, [q, exclude])

  const pick = (c: Contact) => {
    setPicked((p) => [...p, c])
    setQ('')
    setOpen(false)
    inputRef.current?.focus()
  }

  return (
    <div className="flex flex-col gap-1.5" data-invite="">
      <div className="flex gap-2">
        <div className="relative min-w-0 flex-1">
          <div className="flex min-h-9 flex-wrap items-center gap-1 rounded-md border bg-background px-1.5 py-1 shadow-xs focus-within:border-ring focus-within:ring-[3px] focus-within:ring-ring/50 dark:bg-input/30">
            {picked.map((p) => (
              <span key={p.id} className="flex h-6 items-center gap-1 rounded-sm bg-muted pr-0.5 pl-1 text-xs" data-picked={p.id}>
                <PersonAvatar name={p.name} color={p.color} size={16} />
                <span className="max-w-[140px] truncate">{p.name}</span>
                <button type="button" aria-label={t('share.unpick', { name: p.name })} onClick={() => setPicked((x) => x.filter((y) => y.id !== p.id))} className="flex size-5 items-center justify-center rounded-sm hover:bg-accent">
                  <X className="size-3" strokeWidth={2} />
                </button>
              </span>
            ))}
            <input
              ref={inputRef}
              value={q}
              onChange={(e) => {
                setQ(e.target.value)
                setOpen(true)
              }}
              onFocus={() => setOpen(true)}
              onBlur={() => setTimeout(() => setOpen(false), 150)}
              onKeyDown={(e) => {
                if (e.key === 'ArrowDown') {
                  e.preventDefault()
                  setOpen(true)
                  setActive((a) => Math.min(results.length - 1, a + 1))
                } else if (e.key === 'ArrowUp') {
                  e.preventDefault()
                  setActive((a) => Math.max(0, a - 1))
                } else if (e.key === 'Enter') {
                  e.preventDefault()
                  if (open && results[active]) pick(results[active])
                } else if (e.key === 'Backspace' && !q && picked.length) setPicked((p) => p.slice(0, -1))
                else if (e.key === 'Escape' && open) {
                  e.stopPropagation()
                  setOpen(false)
                }
              }}
              role="combobox"
              aria-expanded={open && results.length > 0}
              aria-controls="share-contacts"
              aria-autocomplete="list"
              aria-label={t('share.invitePlaceholder')}
              placeholder={picked.length ? '' : t('share.invitePlaceholder')}
              className="h-7 min-w-[120px] flex-1 bg-transparent px-1 text-[13px] outline-none placeholder:text-muted-foreground"
              data-invite-input=""
            />
          </div>
          {open && results.length > 0 && (
            <ul id="share-contacts" role="listbox" aria-label={t('share.contacts')} className="absolute inset-x-0 top-full z-50 mt-1 max-h-64 overflow-y-auto rounded-md border bg-popover p-1 text-popover-foreground shadow-md" data-contacts="">
              {results.map((c, i) => (
                <li
                  key={c.id}
                  role="option"
                  aria-selected={i === active}
                  data-contact={c.email ?? c.id}
                  onMouseDown={(e) => {
                    e.preventDefault()
                    pick(c)
                  }}
                  onMouseEnter={() => setActive(i)}
                  className={cn('flex cursor-default items-center gap-2.5 rounded-sm px-2 py-1.5', i === active && 'bg-accent')}
                >
                  <PersonAvatar name={c.name} color={c.color} size={24} />
                  <span className="flex min-w-0 flex-col">
                    <span className="truncate text-[13px] leading-5">{c.name}</span>
                    {c.email && c.email !== c.name && <span className="truncate text-xs leading-4 text-muted-foreground">{c.email}</span>}
                  </span>
                </li>
              ))}
            </ul>
          )}
        </div>
        {picked.length > 0 && <RoleSelect value={role} onChange={setRole} width={150} label={t('share.inviteRole')} commenter={caps.commenter} />}
      </div>
      {picked.length > 0 && (
        <div className="flex items-center justify-between gap-3">
          <p className="text-xs leading-5 text-muted-foreground">{caps.invite ? t('share.inviteNote') : t('share.invitePreparedNote')}</p>
          <Button
            className="h-8 shrink-0 gap-1.5 px-3 text-[13px]"
            disabled={busy}
            data-invite-send=""
            onClick={async () => {
              setBusy(true)
              try {
                await onInvite(picked, role)
                setPicked([])
              } finally {
                setBusy(false)
              }
            }}
          >
            <UserPlus className="size-4" strokeWidth={1.75} />
            {caps.invite ? t('share.invite') : t('share.prepare')}
          </Button>
        </div>
      )}
    </div>
  )
}

/* Safety number */

function SafetyNumber({ doc, member }: { doc: DocEntry; member: Member }) {
  const t = useT()
  const [groups, setGroups] = useState<string[] | null>(null)
  const [byAccount, setByAccount] = useState(false)
  useEffect(() => {
    let alive = true
    void (async () => {
      // Both account keys known (signed in, invited by account): the number of the two accounts, like Signal.
      const own = account3.ready() ? await account3.own()?.().catch(() => null) : null
      const theirs = member.fingerprint ?? null
      if (own && theirs) {
        const g = await safetyNumber(own, theirs)
        if (alive) {
          setGroups(g)
          setByAccount(true)
        }
        return
      }
      const g = await safetyNumber(doc.keys.verifyKey, member.publicKey ?? `${doc.id}:${member.person.id}`)
      if (alive) setGroups(g)
    })()
    return () => {
      alive = false
    }
  }, [doc.keys.verifyKey, doc.id, member.publicKey, member.fingerprint, member.person.id])
  return (
    <div className="flex flex-col gap-3 rounded-lg border bg-muted/40 p-3" data-safety={member.person.id}>
      <p className="text-xs leading-5 text-muted-foreground">{byAccount || member.publicKey ? t('share.safetyText', { name: member.person.name }) : t('share.safetyNoKey', { name: member.person.name })}</p>
      <div className="grid grid-cols-4 gap-x-4 gap-y-1.5 font-mono text-[13px] tracking-wide tabular-nums" aria-label={t('share.safetyNumber')} data-safety-number="">
        {(groups ?? Array.from({ length: 12 }, () => '·····')).map((g, i) => (
          <span key={i}>{g}</span>
        ))}
      </div>
      <div className="flex items-center justify-between gap-2">
        <span className="flex items-center gap-1.5 text-xs text-muted-foreground">
          {member.verified ? <ShieldCheck className="size-3.5 text-foreground" strokeWidth={1.75} /> : null}
          {member.verified ? t('share.verified') : t('share.notVerified')}
        </span>
        <Button
          variant="outline"
          size="sm"
          className="h-7 px-2.5 text-xs"
          data-verify=""
          onClick={() => setMembers(doc.id, doc.members.map((m) => (m.person.id === member.person.id ? { ...m, verified: !m.verified } : m)))}
        >
          {member.verified ? t('share.unverify') : t('share.markVerified')}
        </Button>
      </div>
    </div>
  )
}

/* Links */

function LinkRow({ doc, link, canShare, caps, onRevoke }: { doc: DocEntry; link: LinkInfo; canShare: boolean; caps: Capabilities; onRevoke: (l: LinkInfo) => void }) {
  const t = useT()
  const [editing, setEditing] = useState(false)
  const expired = isExpired(link)
  // Links with a server record keep the date they were made with; older password links can change it (client-side).
  const expiryEditable = canShare && !link.recordId && (link.passwordProtected || !!link.serverId)
  return (
    <li className={cn('flex flex-col gap-2 rounded-lg border p-3', expired && 'bg-muted/40')} data-link={link.id}>
      <div className="flex gap-2">
        <Input readOnly value={displayLink(link.url, t)} aria-label={t('share.link')} className="h-9 min-w-0 flex-1 font-mono text-xs md:text-xs" />
        <Button variant="outline" className="h-9 gap-1.5 px-3 text-[13px]" onClick={() => copy(link.url)} disabled={expired}>
          <Copy className="size-4" strokeWidth={1.75} />
          {t('share.copy')}
        </Button>
      </div>
      <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-muted-foreground">
        <span className="flex items-center gap-1.5 text-foreground">
          <Link2 className="size-3.5" strokeWidth={1.75} />
          {t('share.anyoneWithLink', { role: roleLabel(link.role, t) })}
        </span>
        {link.passwordProtected && (
          <span className="flex items-center gap-1">
            <KeyRound className="size-3.5" strokeWidth={1.75} />
            {t('share.password')}
          </span>
        )}
        {link.expiresAt != null && (
          <span className={cn('flex items-center gap-1', expired && 'text-destructive')} data-link-expiry={isoDay(link.expiresAt)}>
            <CalendarClock className="size-3.5" strokeWidth={1.75} />
            {expired ? t('share.expired') : t('share.expiresOn', { date: formatDate(link.expiresAt) })}
          </span>
        )}
        {canShare && (
          <span className="ml-auto flex items-center gap-1">
            {expiryEditable && (
              <Button variant="ghost" size="sm" className="h-7 gap-1.5 px-2 text-xs" onClick={() => setEditing((e) => !e)} aria-expanded={editing} data-link-expiry-edit="">
                <CalendarClock className="size-3.5" strokeWidth={1.75} />
                {t('share.expiryShort')}
              </Button>
            )}
            <Button variant="ghost" size="sm" className="h-7 gap-1.5 px-2 text-xs text-destructive hover:text-destructive" onClick={() => onRevoke(link)} data-link-revoke="">
              <Trash2 className="size-3.5" strokeWidth={1.75} />
              {t('share.revoke')}
            </Button>
          </span>
        )}
      </div>
      {editing && (
        <ExpiryPicker
          value={link.expiresAt}
          onChange={async (v) => {
            try {
              if (link.passwordProtected && link.slot && caps.linkExpiry) await backend().setLinkExpiry!({ docId: doc.id, keys: doc.keys, slot: link.slot, expiresAt: v })
              await setLinks(doc.id, doc.links.map((l) => (l.id === link.id ? { ...l, expiresAt: v } : l)))
              setEditing(false)
              toast.success(v ? t('share.expirySet', { date: formatDate(v) }) : t('share.expiryRemoved'))
            } catch (e) {
              toast.error(t('share.expiryFailed'), { description: e instanceof Error ? e.message : String(e) })
            }
          }}
        />
      )}
    </li>
  )
}

function ExpiryPicker({ value, onChange }: { value: number | null; onChange: (v: number | null) => void }) {
  const t = useT()
  const tomorrow = isoDay(Date.now() + 86400000)
  const [d, setD] = useState(value ? isoDay(value) : isoDay(Date.now() + 7 * 86400000))
  return (
    <div className="flex flex-wrap items-center gap-2" data-expiry-picker="">
      <Input type="date" min={tomorrow} value={d} onChange={(e) => setD(e.target.value)} aria-label={t('share.expiryDate')} className="h-8 w-[170px] text-[13px] md:text-[13px]" />
      {[7, 30, 90].map((n) => (
        <Button key={n} variant="outline" size="sm" className="h-8 px-2.5 text-xs" onClick={() => setD(isoDay(Date.now() + n * 86400000))}>
          {t('share.inDays', { n })}
        </Button>
      ))}
      <span className="flex-1" />
      {value != null && (
        <Button variant="ghost" size="sm" className="h-8 px-2.5 text-xs" onClick={() => onChange(null)}>
          {t('share.noExpiry')}
        </Button>
      )}
      <Button size="sm" className="h-8 px-3 text-xs" disabled={!d || d < tomorrow} onClick={() => onChange(endOfDay(d))}>
        {t('common.apply')}
      </Button>
    </div>
  )
}

function ShareBody({ doc, onDone, onRevokeAll, onRotate }: { doc: DocEntry; onDone: () => void; onRevokeAll?: () => Promise<void>; onRotate?: () => Promise<StoredKeys> }) {
  const t = useT()
  const [confirmRevoke, setConfirmRevoke] = useState(false)
  const [confirmSingle, setConfirmSingle] = useState<LinkInfo | null>(null)
  const owner = doc.owner.id === me().id
  const canShare = canWrite(doc.keys)
  const caps = useMemo(() => capabilities(), [])
  const [ready, setReady] = useState<ShareReadiness>(() => links3.readiness(doc.id))
  useEffect(() => links3.onReadiness((id, st) => id === doc.id && setReady(st)), [doc.id])
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [checking, setChecking] = useState<string | null>(null)
  const links = doc.links as LinkInfo[]

  const [creating, setCreating] = useState(links.length === 0 && canShare)
  const [linkRole, setLinkRole] = useState<LinkRole>('viewer')
  const [pwOn, setPwOn] = useState(false)
  const [pw, setPw] = useState('')
  const [showPw, setShowPw] = useState(false)
  const [expOn, setExpOn] = useState(false)
  const [expDay, setExpDay] = useState(isoDay(Date.now() + 7 * 86400000))
  const expiryPossible = pwOn || caps.keyLinkExpiry

  // Expired password links are revoked when the dialog opens.
  useEffect(() => {
    if (!canShare) return
    void enforceLinkExpiry(doc.id).then((r) => r.length && toast(t('share.expiredRevoked', { n: r.length })))
  }, [doc.id, canShare]) // eslint-disable-line react-hooks/exhaustive-deps

  const changeRole = async (m: Member, role: LinkRole) => {
    try {
      if (m.memberId && caps.roles) await backend().setMemberRole!({ docId: doc.id, keys: doc.keys, memberId: m.memberId, role })
      await setMembers(doc.id, doc.members.map((x) => (x.person.id === m.person.id ? { ...x, role } : x)))
    } catch (e) {
      toast.error(t('share.roleFailed'), { description: e instanceof Error ? e.message : String(e) })
    }
  }
  const removeMember = async (m: Member) => {
    try {
      let keys: StoredKeys | undefined
      if (m.memberId && backend().removeMember) keys = (await backend().removeMember!({ docId: doc.id, keys: doc.keys, memberId: m.memberId })).keys
      await patchDoc(doc.id, (d) => ({ members: d.members.filter((x) => x.person.id !== m.person.id), ...(keys ? { keys } : {}) }))
      toast(t('share.removed', { name: m.person.name }))
    } catch (e) {
      toast.error(t('share.removeFailed'), { description: e instanceof Error ? e.message : String(e) })
    }
  }

  const invite = async (people: Contact[], role: LinkRole) => {
    const added: Member[] = []
    for (const c of people) {
      let memberId: string | undefined
      let publicKey = c.publicKey
      let status: Member['status'] = 'prepared'
      let fingerprint: string | undefined
      if (caps.invite) {
        try {
          if (backend().inviteMember) {
            const r = await backend().inviteMember!({ docId: doc.id, keys: doc.keys, contact: c, role })
            memberId = r.memberId
            publicKey = r.publicKey ?? publicKey
          } else {
            const r = await account3.invite()!({ doc: { id: doc.id, title: doc.title, app: doc.app }, userId: c.id, role, name: c.name, fromName: me().name })
            publicKey = r.memberKey
            fingerprint = r.fingerprint
          }
          status = 'invited'
        } catch (e) {
          toast.error(t('share.inviteFailed', { name: c.name }), { description: e instanceof Error ? e.message : String(e) })
          continue
        }
      }
      added.push({ person: { id: c.id, name: c.name, email: c.email, color: c.color ?? '#52525b' }, role, status, addedAt: Date.now(), ...(memberId ? { memberId } : {}), ...(publicKey ? { publicKey } : {}), ...(fingerprint ? { fingerprint } : {}) })
    }
    if (!added.length) return
    await setMembers(doc.id, [...doc.members.filter((m) => !added.some((a) => a.person.id === m.person.id)), ...added])
    toast.success(caps.invite ? t('share.invited', { n: added.length }) : t('share.prepared', { n: added.length }))
  }

  const createLink = async () => {
    if (pwOn && pw.length < 6) {
      setError(t('share.passwordTooShort'))
      return
    }
    setError(null)
    setBusy(true)
    try {
      const role: LinkRole = linkRole === 'editor' ? 'editor' : linkRole === 'commenter' && caps.commenter ? 'commenter' : 'viewer'
      const expiresAt = expOn && expiryPossible ? endOfDay(expDay) : null
      const create3 = links3.create()
      if (create3) {
        // Protocol 3: every link has its own server record (role, expiry, password, revoke alone).
        const link = await create3({ doc: { id: doc.id, keys: doc.keys, app: doc.app }, role, expiresAt, password: pwOn ? pw : undefined, user: me() })
        await setLinks(doc.id, [...doc.links, link])
        setCreating(false)
        setPw('')
        setPwOn(false)
        setShowPw(false)
        setExpOn(false)
        setLinkRole('viewer')
        await copy(link.url, t('share.linkCreated'))
        return
      }
      let url: string
      let slot: string | undefined
      let serverId: string | undefined
      if (pwOn) {
        slot = newSlot()
        await createPasswordLink({ docId: doc.id, keys: doc.keys, password: pw, slot, edit: role === 'editor' })
        if (expiresAt && caps.linkExpiry) await backend().setLinkExpiry!({ docId: doc.id, keys: doc.keys, slot, expiresAt })
        url = `${linkOrigin()}/d/${doc.id}${passwordFragment(slot, doc.app)}`
      } else if (backend().createKeyLink && (expiresAt || role === 'commenter')) {
        const r = await backend().createKeyLink!({ docId: doc.id, keys: doc.keys, role, expiresAt })
        serverId = r.linkId
        url = `${linkOrigin()}/d/${doc.id}${r.fragment}`
      } else {
        url = `${linkOrigin()}/d/${doc.id}${keyFragment(doc.keys, role === 'editor' ? 'editor' : 'viewer', doc.app)}`
      }
      const link: LinkInfo = { id: randomId(6), role, url, passwordProtected: pwOn, ...(slot ? { slot } : {}), ...(serverId ? { serverId } : {}), expiresAt, createdAt: Date.now() }
      await setLinks(doc.id, [...doc.links, link])
      setCreating(false)
      setPw('')
      setPwOn(false)
      setShowPw(false)
      setExpOn(false)
      setLinkRole('viewer')
      await copy(link.url, t('share.linkCreated'))
    } catch (e) {
      setError(e instanceof TypeError ? t('share.offlinePassword') : e instanceof Error ? e.message : String(e))
    } finally {
      setBusy(false)
    }
  }

  const revoke = async (l: LinkInfo) => {
    const revoke3 = links3.revoke()
    if (l.recordId && revoke3) {
      try {
        await revoke3({ doc: { id: doc.id, keys: doc.keys }, link: l })
      } catch (e) {
        toast.error(t('share.revokeFailed'), { description: e instanceof Error ? e.message : String(e) })
        return
      }
    } else if (l.passwordProtected && l.slot) {
      try {
        await deletePasswordLink({ docId: doc.id, keys: doc.keys, slot: l.slot })
      } catch (e) {
        toast.error(t('share.revokeFailed'), { description: e instanceof Error ? e.message : String(e) })
        return
      }
    } else if (l.serverId && backend().revokeLink) {
      try {
        await backend().revokeLink!({ docId: doc.id, keys: doc.keys, linkId: l.serverId })
      } catch (e) {
        toast.error(t('share.revokeFailed'), { description: e instanceof Error ? e.message : String(e) })
        return
      }
    } else {
      // The key travels in the link itself: only new keys lock it out.
      setConfirmSingle(l)
      return
    }
    const rest = doc.links.filter((x) => x.id !== l.id)
    await setLinks(doc.id, rest)
    if (rest.length === 0) setCreating(true)
    toast(t('share.revoked'), { description: l.passwordProtected ? t('share.revokedPassword') : undefined })
  }

  /** Revoke one key link: new keys, then the other key links again (new URLs). Password links end too. */
  const revokeByRotation = async (l: LinkInfo) => {
    if (!onRotate) return
    setBusy(true)
    try {
      const keys = await onRotate()
      const keep = (doc.links as LinkInfo[]).filter((x) => x.id !== l.id && !x.passwordProtected && !x.serverId)
      const dropped = (doc.links as LinkInfo[]).filter((x) => x.id !== l.id && (x.passwordProtected || x.serverId)).length
      const renewed: LinkInfo[] = keep.map((x) => ({ ...x, url: `${linkOrigin()}/d/${doc.id}${keyFragment(keys, x.role === 'editor' ? 'editor' : 'viewer', doc.app)}`, createdAt: Date.now() }))
      await patchDoc(doc.id, { keys, links: renewed })
      setConfirmSingle(null)
      toast.success(t('share.revokedRotated'), { description: renewed.length || dropped ? t('share.revokedRotatedText', { n: renewed.length, m: dropped }) : undefined })
    } catch (e) {
      toast.error(t('share.revokeFailed'), { description: e instanceof Error ? e.message : String(e) })
    } finally {
      setBusy(false)
    }
  }

  return (
    <>
      <DialogHeader className="gap-1.5">
        <DialogTitle className="text-base font-semibold">{t('share.title', { title: doc.title })}</DialogTitle>
        <DialogDescription className="text-[13px] leading-5">{t('share.description')}</DialogDescription>
        {ready !== 'ready' && (
          <p className="mt-1 rounded-md bg-muted px-3 py-2 text-xs leading-5" role="status" data-share-readiness={ready}>
            {t(`share.ready.${ready}` as I18nKey)}
          </p>
        )}
      </DialogHeader>

      {canShare && <InviteBox doc={doc} caps={caps} onInvite={invite} />}

      <div className="flex flex-col gap-2.5">
        <div className="text-xs text-muted-foreground">{t('share.people')}</div>
        <ul className="flex flex-col gap-2.5" aria-label={t('share.people')}>
          <li className="flex items-center gap-3">
            <PersonAvatar name={doc.owner.name} color={doc.owner.color} size={32} />
            <div className="flex min-w-0 flex-1 flex-col">
              <span className="text-[13px] leading-5 font-medium">{owner ? t('common.you') : doc.owner.name}</span>
              <span className="truncate text-xs text-muted-foreground">{doc.owner.email ?? (owner ? t('share.thisAccount') : '')}</span>
            </div>
            <span className="pr-1 text-[13px] text-muted-foreground">{owner || doc.owner.id !== 'unknown' ? t('share.owner') : ''}</span>
          </li>
          {doc.members.map((m) => {
            const isMe = m.person.id === me().id
            return (
              <li key={m.person.id} className="flex flex-col gap-2" data-member={m.person.email ?? m.person.id}>
                <div className="flex items-center gap-3">
                  <PersonAvatar name={m.person.name} color={m.person.color} size={32} />
                  <div className="flex min-w-0 flex-1 flex-col">
                    <span className="flex items-center gap-1.5 text-[13px] leading-5 font-medium">
                      <span className="truncate">{isMe ? t('common.you') : m.person.name}</span>
                      {m.verified && (
                        <Tip label={t('share.verified')}>
                          <span className="flex size-4 items-center justify-center" aria-label={t('share.verified')}>
                            <ShieldCheck className="size-3.5" strokeWidth={1.75} />
                          </span>
                        </Tip>
                      )}
                      {m.status === 'prepared' && (
                        <Tip label={t('share.preparedTip')}>
                          <Badge variant="outline" className="h-4 rounded-sm px-1 text-[10px] leading-none font-medium" data-member-status="prepared">
                            {t('share.preparedBadge')}
                          </Badge>
                        </Tip>
                      )}
                      {m.status === 'invited' && (
                        <Badge variant="outline" className="h-4 rounded-sm px-1 text-[10px] leading-none font-medium" data-member-status="invited">
                          {t('share.invitedBadge')}
                        </Badge>
                      )}
                    </span>
                    <span className="truncate text-xs text-muted-foreground">{m.person.email}</span>
                  </div>
                  <IconButton icon={ShieldCheck} label={t('share.checkSafety', { name: m.person.name })} size={28} active={checking === m.person.id} onClick={() => setChecking((c) => (c === m.person.id ? null : m.person.id))} data-safety-toggle={m.person.id} />
                  {owner || canShare ? (
                    <RoleSelect value={m.role === 'owner' ? 'editor' : m.role} onChange={(r) => changeRole(m, r)} width={150} label={t('share.roleOf', { name: m.person.name })} allowRemove onRemove={() => removeMember(m)} commenter={caps.commenter} />
                  ) : (
                    <span className="pr-1 text-[13px] text-muted-foreground">{roleLabel(m.role, t)}</span>
                  )}
                </div>
                {checking === m.person.id && <SafetyNumber doc={doc} member={m} />}
              </li>
            )
          })}
        </ul>
      </div>

      <Separator />

      <div className="flex flex-col gap-3">
        <div className="flex items-center justify-between">
          <div className="text-[13px] font-medium">{t('share.links')}</div>
          {canShare && !creating && (
            <Button variant="ghost" size="sm" className="h-7 gap-1.5 px-2 text-[13px]" onClick={() => setCreating(true)}>
              <Plus className="size-4" strokeWidth={1.75} />
              {t('share.newLink')}
            </Button>
          )}
        </div>

        {links.length > 0 && (
          <ul className="flex flex-col gap-2" aria-label={t('share.activeLinks')}>
            {links.map((l) => (
              <LinkRow key={l.id} doc={doc} link={l} canShare={canShare} caps={caps} onRevoke={revoke} />
            ))}
          </ul>
        )}

        {confirmSingle && (
          <div className="flex flex-col gap-2 rounded-lg border p-3" data-confirm-single="">
            <p className="text-xs leading-5">{onRotate ? t('share.singleRevokeText') : t('share.singleRevokeOpenDoc')}</p>
            <div className="flex justify-end gap-2">
              <Button variant="ghost" className="h-8 px-3 text-[13px]" onClick={() => setConfirmSingle(null)}>
                {t('common.cancel')}
              </Button>
              {onRotate && (
                <Button variant="destructive" className="h-8 px-3 text-[13px]" disabled={busy} onClick={() => revokeByRotation(confirmSingle)}>
                  {t('share.singleRevokeConfirm')}
                </Button>
              )}
            </div>
          </div>
        )}

        {canShare && creating && (
          <div className="flex flex-col gap-3" data-link-form="">
            <div className="flex items-center justify-between gap-3">
              <span className="text-[13px]">{t('share.anyoneWithTheLink')}</span>
              <RoleSelect value={linkRole} onChange={setLinkRole} label={t('share.linkRole')} commenter={caps.commenter} />
            </div>
            <div className="flex items-start justify-between gap-4 pt-1">
              <div className="flex flex-col gap-0.5">
                <span className="text-[13px] font-medium">{t('share.requirePassword')}</span>
                <span className="text-xs text-muted-foreground">{t('share.requirePasswordText')}</span>
              </div>
              <Switch checked={pwOn} onCheckedChange={setPwOn} aria-label={t('share.requirePassword')} className="mt-0.5" />
            </div>
            {pwOn && (
              <div className="relative">
                <Input
                  type={showPw ? 'text' : 'password'}
                  value={pw}
                  onChange={(e) => setPw(e.target.value)}
                  aria-label={t('share.password')}
                  placeholder={t('share.passwordPlaceholder')}
                  autoComplete="new-password"
                  className="h-9 pr-10 text-[13px] md:text-[13px]"
                />
                <div className="absolute inset-y-0 right-1 flex items-center">
                  <IconButton icon={showPw ? EyeOff : Eye} label={showPw ? t('share.hidePassword') : t('share.showPassword')} size={28} onClick={() => setShowPw((s) => !s)} />
                </div>
              </div>
            )}
            <Tip label={expiryPossible ? undefined : t('share.expiryNeedsPassword')}>
              <div className={cn('flex items-start justify-between gap-4 pt-1', !expiryPossible && 'opacity-60')} data-expiry-row="" aria-disabled={!expiryPossible || undefined}>
                <div className="flex flex-col gap-0.5">
                  <span className="text-[13px] font-medium">{t('share.expiry')}</span>
                  <span className="text-xs text-muted-foreground">{expiryPossible ? (caps.linkExpiry || caps.keyLinkExpiry ? t('share.expiryServer') : t('share.expiryClient')) : t('share.expiryNeedsPassword')}</span>
                </div>
                <Switch checked={expOn && expiryPossible} disabled={!expiryPossible} onCheckedChange={setExpOn} aria-label={t('share.expiry')} className="mt-0.5" />
              </div>
            </Tip>
            {expOn && expiryPossible && (
              <div className="flex flex-wrap items-center gap-2">
                <Input type="date" min={isoDay(Date.now() + 86400000)} value={expDay} onChange={(e) => setExpDay(e.target.value)} aria-label={t('share.expiryDate')} className="h-8 w-[170px] text-[13px] md:text-[13px]" data-expiry-input="" />
                {[7, 30, 90].map((n) => (
                  <Button key={n} variant="outline" size="sm" className="h-8 px-2.5 text-xs" onClick={() => setExpDay(isoDay(Date.now() + n * 86400000))}>
                    {t('share.inDays', { n })}
                  </Button>
                ))}
              </div>
            )}
            {error && (
              <p role="alert" className="text-xs text-destructive">
                {error}
              </p>
            )}
            <div className="flex justify-end gap-2">
              {links.length > 0 && (
                <Button variant="ghost" className="h-9 px-3 text-[13px]" onClick={() => setCreating(false)}>
                  {t('common.cancel')}
                </Button>
              )}
              <Button variant="outline" className="h-9 gap-1.5 px-3 text-[13px]" onClick={createLink} disabled={busy}>
                <Link2 className="size-4" strokeWidth={1.75} />
                {t('share.createLink')}
              </Button>
            </div>
          </div>
        )}
        {!canShare && <p className="text-xs text-muted-foreground">{t('share.readOnlyNoLinks')}</p>}
      </div>

      {canShare && onRevokeAll && links.length > 0 && (
        <div className="flex flex-col gap-2 rounded-lg border p-3" data-revoke-all="">
          {confirmRevoke ? (
            <>
              <p className="text-xs leading-5">{t('share.revokeAllText')}</p>
              <div className="flex justify-end gap-2">
                <Button variant="ghost" className="h-8 px-3 text-[13px]" onClick={() => setConfirmRevoke(false)}>
                  {t('common.cancel')}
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
                      toast.success(t('share.revokedAll'), { description: t('share.revokedAllText') })
                    } catch (e) {
                      toast.error(t('share.revokeFailed'), { description: e instanceof Error ? e.message : String(e) })
                    } finally {
                      setBusy(false)
                    }
                  }}
                >
                  {t('share.renewKeys')}
                </Button>
              </div>
            </>
          ) : (
            <div className="flex items-center justify-between gap-3">
              <span className="text-xs text-muted-foreground">{t('share.leaked')}</span>
              <Button variant="outline" className="h-8 px-3 text-[13px]" onClick={() => setConfirmRevoke(true)}>
                {t('share.revokeAll')}
              </Button>
            </div>
          )}
        </div>
      )}

      <div className="flex items-center justify-between gap-3 pt-1">
        <span className="flex items-center gap-1.5 text-xs text-muted-foreground">
          <Lock className="size-3.5" strokeWidth={1.75} />
          {t('common.e2eLong')}
        </span>
        <Button className="h-9 gap-1.5 px-4 text-[13px]" onClick={onDone}>
          <Check className="size-4" strokeWidth={1.75} />
          {t('common.done')}
        </Button>
      </div>
    </>
  )
}

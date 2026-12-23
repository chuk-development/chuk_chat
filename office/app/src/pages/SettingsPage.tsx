import { ArrowLeft, BookUser, Eye, EyeOff, Keyboard, Monitor, Palette, Plus, Sparkles, Trash2, Type, User } from 'lucide-react'
import { useState, type ReactNode } from 'react'
import { useNavigate } from 'react-router'

import { shortcutTable } from '@/commands/shortcuts'
import { IconButton, PersonAvatar } from '@/components/shell/common'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Kbd } from '@/components/ui/kbd'
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select'
import { Switch } from '@/components/ui/switch'
import type { AppId } from '@/integration/types'
import { APP_ORDER, appLabel } from '@/lib/apps'
import { useT, useTr } from '@/lib/i18n'
import { addContact, removeContact } from '@/stores/contacts'
import { cn } from '@/lib/utils'
import { AI_MODELS, FONTS, updateAi, updateSettings, useSettings, type AiProviderKind, type Language } from '@/stores/settings'
import { THEME_ORDER, THEMES, resolveTheme, type ThemeId } from '@/themes/themes'

function Section({ id, icon: Icon, title, text, children }: { id: string; icon: typeof Palette; title: string; text?: string; children: ReactNode }) {
  return (
    <section id={id} aria-labelledby={`${id}-h`} className="flex flex-col gap-4 border-b py-8 last:border-b-0">
      <div className="flex flex-col gap-1">
        <h2 id={`${id}-h`} className="flex items-center gap-2 text-[15px] font-semibold">
          <Icon className="size-4" strokeWidth={1.75} />
          {title}
        </h2>
        {text && <p className="text-[13px] leading-5 text-muted-foreground">{text}</p>}
      </div>
      {children}
    </section>
  )
}

function Field({ label, text, children, htmlFor }: { label: string; text?: string; children: ReactNode; htmlFor?: string }) {
  return (
    <div className="flex items-start justify-between gap-6 max-sm:flex-col max-sm:gap-2">
      <div className="flex min-w-0 flex-col gap-0.5">
        <label htmlFor={htmlFor} className="text-[13px] font-medium">
          {label}
        </label>
        {text && <span className="text-xs leading-5 text-muted-foreground">{text}</span>}
      </div>
      <div className="shrink-0 max-sm:w-full">{children}</div>
    </div>
  )
}

/** Small preview of a theme: title bar, ribbon, page. */
function ThemePreview({ id }: { id: ThemeId }) {
  const t = THEMES[id].tokens
  return (
    <span aria-hidden className="flex h-[76px] w-full flex-col overflow-hidden rounded-md border" style={{ background: t.background, borderColor: t.border }}>
      <span className="flex h-3.5 items-center gap-1 border-b px-1.5" style={{ borderColor: t.border }}>
        <span className="size-1.5 rounded-[2px]" style={{ background: THEMES[id].accents?.docs ?? '#2563eb' }} />
        <span className="h-1 w-8 rounded-full" style={{ background: t.foreground, opacity: 0.7 }} />
        <span className="ml-auto h-1.5 w-4 rounded-[2px]" style={{ background: t.primary }} />
      </span>
      <span className="flex h-3 items-center gap-1 border-b px-1.5" style={{ borderColor: t.border }}>
        {[0, 1, 2, 3].map((i) => (
          <span key={i} className="h-1 w-3 rounded-full" style={{ background: t['muted-foreground'], opacity: 0.6 }} />
        ))}
      </span>
      <span className="flex flex-1 justify-center pt-1.5" style={{ background: t.canvas }}>
        <span className="flex w-1/2 flex-col gap-1 rounded-t-[2px] border p-1.5" style={{ background: t.page, borderColor: t['page-border'] }}>
          <span className="h-1 w-3/4 rounded-full" style={{ background: t['page-foreground'] }} />
          <span className="h-0.5 w-full rounded-full" style={{ background: t['page-muted'] }} />
          <span className="h-0.5 w-5/6 rounded-full" style={{ background: t['page-muted'] }} />
        </span>
      </span>
    </span>
  )
}

export function SettingsPage() {
  const t = useT()
  const tr = useTr()
  const navigate = useNavigate()
  const s = useSettings((x) => x)
  const [cName, setCName] = useState('')
  const [cMail, setCMail] = useState('')
  const [showKey, setShowKey] = useState(false)
  const [scApp, setScApp] = useState<AppId>('docs')
  const effective = resolveTheme(s.theme)
  const lang = s.language

  const nav = [
    ['appearance', t('settings.appearance')],
    ['profile', t('settings.profile')],
    ['contacts', t('settings.contacts')],
    ['editor', t('settings.editor')],
    ['ai', t('settings.ai')],
    ['shortcuts', t('settings.shortcuts')],
  ]

  return (
    <div className="flex h-full min-h-0 flex-col bg-background" data-page="settings">
      <header className="flex h-14 shrink-0 items-center gap-3 border-b px-4 lg:px-6">
        <IconButton icon={ArrowLeft} label={t('settings.back')} size={32} onClick={() => (window.history.length > 1 ? navigate(-1) : navigate('/'))} />
        <h1 className="text-[15px] font-semibold">{t('settings.title')}</h1>
      </header>
      <div className="min-h-0 flex-1 overflow-y-auto">
        <div className="mx-auto flex max-w-[1000px] gap-10 px-6 lg:px-10">
          <nav className="sticky top-0 hidden w-48 shrink-0 flex-col gap-0.5 self-start pt-8 md:flex" aria-label={t('settings.title')}>
            {nav.map(([id, label]) => (
              <a key={id} href={`#${id}`} onClick={(e) => { e.preventDefault(); document.getElementById(id)?.scrollIntoView({ behavior: 'smooth' }) }} className="flex h-8 items-center rounded-md px-2.5 text-[13px] text-muted-foreground outline-none hover:bg-accent hover:text-foreground focus-visible:ring-2 focus-visible:ring-ring">
                {label}
              </a>
            ))}
          </nav>
          <div className="min-w-0 flex-1 pb-16">
            <Section id="appearance" icon={Palette} title={t('settings.appearance')}>
              <div role="radiogroup" aria-label={t('settings.theme')} className="grid grid-cols-[repeat(auto-fill,minmax(150px,1fr))] gap-3">
                <button
                  type="button"
                  role="radio"
                  aria-checked={s.theme === 'system'}
                  data-theme-card="system"
                  onClick={() => updateSettings({ theme: 'system' })}
                  className={cn('flex flex-col gap-2 rounded-lg border p-2 text-left outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring', s.theme === 'system' && 'border-foreground ring-1 ring-foreground')}
                >
                  <span className="flex h-[76px] w-full overflow-hidden rounded-md border">
                    <span className="flex-1" style={{ background: THEMES.light.tokens.canvas }} />
                    <span className="flex-1" style={{ background: THEMES.dark.tokens.canvas }} />
                  </span>
                  <span className="flex flex-col gap-0.5 px-0.5">
                    <span className="flex items-center gap-2 text-[13px] font-medium">
                      <Monitor className="size-3.5" strokeWidth={1.75} />
                      {t('settings.themeSystem')}
                    </span>
                    <span className="text-xs leading-4 text-muted-foreground">{t('settings.themeSystemText')}</span>
                  </span>
                </button>
                {THEME_ORDER.map((id) => (
                  <button
                    key={id}
                    type="button"
                    role="radio"
                    aria-checked={s.theme === id}
                    data-theme-card={id}
                    onClick={() => updateSettings({ theme: id })}
                    className={cn('flex flex-col gap-2 rounded-lg border p-2 text-left outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring', s.theme === id && 'border-foreground ring-1 ring-foreground')}
                  >
                    <ThemePreview id={id} />
                    <span className="flex flex-col gap-0.5 px-0.5">
                      <span className="text-[13px] font-medium">{lang === 'en' ? THEMES[id].labelEn : THEMES[id].label}</span>
                      <span className="text-xs leading-4 text-muted-foreground">{lang === 'en' ? (THEMES[id].descriptionEn ?? THEMES[id].description) : THEMES[id].description}</span>
                    </span>
                  </button>
                ))}
              </div>
              <Field label={t('settings.darkPaper')} text={t('settings.darkPaperText')} htmlFor="dark-paper">
                <Switch id="dark-paper" checked={s.darkPaper} onCheckedChange={(c) => updateSettings({ darkPaper: c })} disabled={!THEMES[effective].dark} />
              </Field>
              <Field label={t('settings.language')} text={t('settings.languageText')}>
                <Select value={s.language} onValueChange={(v) => updateSettings({ language: v as Language })}>
                  <SelectTrigger className="h-9 w-48 text-[13px]" aria-label={t('settings.language')}>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="de" className="text-[13px]">
                      Deutsch
                    </SelectItem>
                    <SelectItem value="en" className="text-[13px]">
                      English
                    </SelectItem>
                  </SelectContent>
                </Select>
              </Field>
            </Section>

            <Section id="profile" icon={User} title={t('settings.profile')} text={t('settings.profileText')}>
              <Field label={t('settings.profileName')} htmlFor="profile-name">
                <div className="flex items-center gap-3">
                  <PersonAvatar name={s.user.name} color={s.user.color} size={32} />
                  <Input id="profile-name" value={s.user.name} onChange={(e) => updateSettings({ user: { ...s.user, name: e.target.value } })} className="h-9 w-56 text-[13px] md:text-[13px]" />
                </div>
              </Field>
            </Section>

            <Section id="contacts" icon={BookUser} title={t('settings.contacts')} text={t('settings.contactsText')}>
              <form
                className="flex flex-wrap items-end gap-2"
                onSubmit={(e) => {
                  e.preventDefault()
                  if (!cName.trim()) return
                  addContact({ name: cName.trim(), ...(cMail.trim() ? { email: cMail.trim() } : {}) })
                  setCName('')
                  setCMail('')
                }}
              >
                <Input value={cName} onChange={(e) => setCName(e.target.value)} placeholder={t('settings.contactName')} aria-label={t('settings.contactName')} className="h-9 w-56 text-[13px] md:text-[13px]" />
                <Input value={cMail} onChange={(e) => setCMail(e.target.value)} type="email" placeholder={t('settings.contactMail')} aria-label={t('settings.contactMail')} className="h-9 w-64 text-[13px] md:text-[13px]" />
                <Button type="submit" variant="outline" className="h-9 gap-1.5 px-3 text-[13px]" disabled={!cName.trim()} data-add-contact="">
                  <Plus className="size-4" strokeWidth={1.75} />
                  {t('settings.contactAdd')}
                </Button>
              </form>
              {s.contacts.length === 0 ? (
                <p className="text-xs text-muted-foreground">{t('settings.contactsEmpty')}</p>
              ) : (
                <ul className="flex flex-col divide-y rounded-lg border" aria-label={t('settings.contacts')}>
                  {s.contacts.map((c) => (
                    <li key={c.id} className="flex items-center gap-3 px-3 py-2" data-contact-row={c.email ?? c.id}>
                      <PersonAvatar name={c.name} color={c.color} size={28} />
                      <span className="flex min-w-0 flex-1 flex-col">
                        <span className="truncate text-[13px] font-medium">{c.name}</span>
                        {c.email && <span className="truncate text-xs text-muted-foreground">{c.email}</span>}
                      </span>
                      <IconButton icon={Trash2} label={t('settings.contactRemove', { name: c.name })} size={28} onClick={() => removeContact(c.id)} />
                    </li>
                  ))}
                </ul>
              )}
            </Section>

            <Section id="editor" icon={Type} title={t('settings.editor')}>
              <Field label={t('settings.defaultFont')} text={t('settings.defaultFontText')}>
                <Select value={s.defaultFont} onValueChange={(v) => updateSettings({ defaultFont: v })}>
                  <SelectTrigger className="h-9 w-48 text-[13px]" aria-label={t('settings.defaultFont')}>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    {FONTS.map((f) => (
                      <SelectItem key={f} value={f} className="text-[13px]" style={{ fontFamily: f === 'Geist' ? undefined : f }}>
                        {f}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              </Field>
            </Section>

            <Section id="ai" icon={Sparkles} title={t('settings.ai')} text={t('settings.aiText')}>
              <Field label={t('settings.aiProvider')} text={s.ai.provider === 'chuk' ? t('settings.aiProviderChuk') : t('settings.aiProviderOwn')}>
                <Select value={s.ai.provider} onValueChange={(v) => updateAi({ provider: v as AiProviderKind })}>
                  <SelectTrigger className="h-9 w-72 text-[13px]" aria-label={t('settings.aiProvider')}>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="chuk" className="text-[13px]">{t('settings.aiChuk')}</SelectItem>
                    <SelectItem value="openai" className="text-[13px]">{t('settings.aiOpenAi')}</SelectItem>
                    <SelectItem value="anthropic" className="text-[13px]">{t('settings.aiAnthropic')}</SelectItem>
                    {(import.meta.env.DEV || import.meta.env.MODE === 'e2e') && (
                      <SelectItem value="test" className="text-[13px]">{t('settings.aiTest')}</SelectItem>
                    )}
                  </SelectContent>
                </Select>
              </Field>
              <Field label={t('settings.aiBaseUrl')} htmlFor="ai-url">
                <Input id="ai-url" value={s.ai.baseUrl} placeholder={s.ai.provider === 'anthropic' ? 'https://api.anthropic.com/v1' : 'https://api.chuk.chat/v1'} onChange={(e) => updateAi({ baseUrl: e.target.value.trim() })} className="h-9 w-72 font-mono text-xs md:text-xs" />
              </Field>
              <Field label={t('settings.aiModel')}>
                <Select value={AI_MODELS.some((m) => m.id === s.ai.model) ? s.ai.model : '__custom'} onValueChange={(v) => v !== '__custom' && updateAi({ model: v })}>
                  <SelectTrigger className="h-9 w-72 text-[13px]" aria-label={t('settings.aiModel')}>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    {AI_MODELS.map((m) => (
                      <SelectItem key={m.id} value={m.id} className="text-[13px]">
                        {m.label}
                      </SelectItem>
                    ))}
                    {!AI_MODELS.some((m) => m.id === s.ai.model) && (
                      <SelectItem value="__custom" className="text-[13px]">
                        {s.ai.model}
                      </SelectItem>
                    )}
                  </SelectContent>
                </Select>
              </Field>
              <Field label={t('settings.aiModelId')} text={t('settings.aiModelIdText')} htmlFor="ai-model-id">
                <Input id="ai-model-id" value={s.ai.model} onChange={(e) => updateAi({ model: e.target.value.trim() })} className="h-9 w-72 font-mono text-xs md:text-xs" />
              </Field>
              <Field label={t('settings.aiKey')} text={t('settings.aiKeyText')} htmlFor="ai-key">
                <div className="relative w-72">
                  <Input id="ai-key" type={showKey ? 'text' : 'password'} autoComplete="off" value={s.ai.apiKey} placeholder="sk-…" onChange={(e) => updateAi({ apiKey: e.target.value.trim() })} className="h-9 pr-10 font-mono text-xs md:text-xs" />
                  <div className="absolute inset-y-0 right-1 flex items-center">
                    <IconButton icon={showKey ? EyeOff : Eye} label={showKey ? t('settings.hideKey') : t('settings.showKey')} size={28} onClick={() => setShowKey((v) => !v)} />
                  </div>
                </div>
              </Field>
            </Section>

            <Section id="shortcuts" icon={Keyboard} title={t('settings.shortcuts')}>
              <div role="tablist" aria-label={t('templates.type')} className="flex w-fit gap-1 rounded-lg bg-muted p-1">
                {APP_ORDER.map((a) => (
                  <button key={a} type="button" role="tab" aria-selected={scApp === a} onClick={() => setScApp(a)} className={cn('h-7 rounded-md px-2.5 text-[13px] outline-none focus-visible:ring-2 focus-visible:ring-ring', scApp === a ? 'bg-background font-medium shadow-xs' : 'text-muted-foreground hover:text-foreground')}>
                    {appLabel(a, lang)}
                  </button>
                ))}
              </div>
              <table className="w-full text-[13px]" data-shortcuts={scApp}>
                <tbody>
                  {shortcutTable(scApp).map((r) => (
                    <tr key={r.label + r.keys} className="border-b last:border-b-0">
                      <td className="py-2 pr-4">{tr(r.label)}</td>
                      <td className="py-2 text-right">
                        <Kbd className="h-6 border bg-muted px-2 font-sans text-xs">{r.keys}</Kbd>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </Section>
          </div>
        </div>
      </div>
    </div>
  )
}

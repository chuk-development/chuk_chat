/*
 * The bell: mentions, replies, new comments in my documents and documents
 * shared with me (local, see stores/notifications.ts). A click opens the
 * document at the thread.
 */
import { AtSign, Bell, CheckCheck, MessageSquare, Reply, Share2 } from 'lucide-react'
import { useState } from 'react'
import { useNavigate } from 'react-router'

import { Button } from '@/components/ui/button'
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover'
import { appLabel } from '@/lib/apps'
import { formatRelative, useLang, useT, type I18nKey } from '@/lib/i18n'
import { cn } from '@/lib/utils'
import { markAllRead, markRead, unreadCount, useNotifications, type NotificationKind, type OfficeNotification } from '@/stores/notifications'

import { AiAvatar, PersonAvatar, Tip } from './common'

const KIND: Record<NotificationKind, { icon: typeof Bell; key: I18nKey }> = {
  mention: { icon: AtSign, key: 'notify.mention' },
  reply: { icon: Reply, key: 'notify.reply' },
  comment: { icon: MessageSquare, key: 'notify.comment' },
  share: { icon: Share2, key: 'notify.share' },
}

type Tab = 'all' | 'mentions'

export function NotificationBell({ size = 32, align = 'end' }: { size?: number; align?: 'start' | 'end' }) {
  const t = useT()
  const lang = useLang()
  const navigate = useNavigate()
  const items = useNotifications((s) => s.items)
  const [open, setOpen] = useState(false)
  const [tab, setTab] = useState<Tab>('all')
  const unread = unreadCount(items)
  const list = tab === 'mentions' ? items.filter((n) => n.kind === 'mention') : items

  const go = (n: OfficeNotification) => {
    markRead(n.id)
    setOpen(false)
    navigate(n.threadId ? `/d/${n.docId}?pane=comments&thread=${encodeURIComponent(n.threadId)}` : `/d/${n.docId}`)
  }

  return (
    <Popover open={open} onOpenChange={setOpen}>
      <Tip label={unread ? t('notify.titleUnread', { n: unread }) : t('notify.title')}>
        <PopoverTrigger asChild>
          <button
            type="button"
            aria-label={unread ? t('notify.titleUnread', { n: unread }) : t('notify.title')}
            data-bell=""
            data-unread-count={unread}
            className="relative inline-flex shrink-0 items-center justify-center rounded-sm text-foreground outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring"
            style={{ width: size, height: size }}
          >
            <Bell className="size-4" strokeWidth={1.75} aria-hidden />
            {unread > 0 && (
              <span className="absolute top-0.5 right-0.5 flex h-4 min-w-4 items-center justify-center rounded-full bg-foreground px-1 text-[10px] leading-none font-semibold text-background tabular-nums" aria-hidden>
                {unread > 9 ? '9+' : unread}
              </span>
            )}
          </button>
        </PopoverTrigger>
      </Tip>
      <PopoverContent align={align} className="w-[360px] gap-0 p-0 max-sm:w-[calc(100vw-16px)]" data-bell-panel="">
        <div className="flex h-11 items-center gap-2 border-b pr-2 pl-4">
          <h2 className="text-[13px] font-semibold">{t('notify.title')}</h2>
          <div className="ml-2 flex items-center gap-0.5" role="radiogroup" aria-label={t('notify.filter')}>
            {(['all', 'mentions'] as Tab[]).map((x) => (
              <button
                key={x}
                type="button"
                role="radio"
                aria-checked={tab === x}
                onClick={() => setTab(x)}
                className={cn('h-7 rounded-md px-2 text-xs outline-none focus-visible:ring-2 focus-visible:ring-ring', tab === x ? 'bg-accent font-medium' : 'text-muted-foreground hover:text-foreground')}
              >
                {x === 'all' ? t('notify.all') : t('notify.mentions')}
              </button>
            ))}
          </div>
          <Button variant="ghost" size="sm" className="ml-auto h-7 gap-1.5 px-2 text-xs" disabled={unread === 0} onClick={() => markAllRead()} data-mark-all="" aria-label={t('notify.markAll')} title={t('notify.markAll')}>
            <CheckCheck className="size-3.5" strokeWidth={1.75} />
            <span className="max-sm:sr-only">{t('notify.markAll')}</span>
          </Button>
        </div>
        <ul className="max-h-[min(440px,70dvh)] overflow-y-auto p-1" aria-label={t('notify.title')}>
          {list.length === 0 && (
            <li className="flex flex-col items-center gap-2 px-6 py-10 text-center">
              <Bell className="size-5 text-muted-foreground" strokeWidth={1.75} />
              <span className="text-[13px] font-medium">{t('notify.empty')}</span>
              <span className="text-xs leading-5 text-muted-foreground">{t('notify.emptyText')}</span>
            </li>
          )}
          {list.map((n) => {
            const k = KIND[n.kind]
            return (
              <li key={n.id}>
                <button type="button" onClick={() => go(n)} className="flex w-full items-start gap-3 rounded-md p-2.5 text-left outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring" data-notification={n.kind} data-read={n.read ? '' : undefined}>
                  <span className="relative mt-0.5 shrink-0">
                    {n.actor.ai ? <AiAvatar size={28} /> : <PersonAvatar name={n.actor.name} color={n.actor.color} size={28} />}
                    <span className="absolute -right-1 -bottom-1 flex size-4 items-center justify-center rounded-full border bg-background">
                      <k.icon className="size-2.5" strokeWidth={2} />
                    </span>
                  </span>
                  <span className="flex min-w-0 flex-1 flex-col gap-0.5">
                    <span className="text-[13px] leading-5">
                      <span className="font-medium">{n.actor.name}</span> {t(k.key)} <span className="font-medium">{n.docTitle}</span>
                    </span>
                    {n.text && <span className="line-clamp-2 text-xs leading-4 text-muted-foreground">{n.text}</span>}
                    <span className="text-[11px] text-muted-foreground">
                      {appLabel(n.app, lang)} · {formatRelative(n.createdAt)}
                    </span>
                  </span>
                  {!n.read && <span className="mt-2 size-2 shrink-0 rounded-full bg-foreground" aria-label={t('notify.unread')} />}
                </button>
              </li>
            )
          })}
        </ul>
      </PopoverContent>
    </Popover>
  )
}

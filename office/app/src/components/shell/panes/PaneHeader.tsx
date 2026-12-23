import { Ellipsis, X, type LucideIcon } from 'lucide-react'
import type { ReactNode } from 'react'

import { t } from '@/lib/i18n'

import { IconButton } from '../common'

export function PaneHeader({ icon: Icon, title, onClose, menu, actions }: { icon: LucideIcon; title: string; onClose?: () => void; menu?: () => void; actions?: ReactNode }) {
  return (
    <div className="flex h-11 shrink-0 items-center gap-2 border-b pr-2 pl-4">
      <span className="flex size-4 items-center justify-center">
        <Icon className="size-4" strokeWidth={1.75} aria-hidden />
      </span>
      <h2 className="text-[13px] font-semibold">{title}</h2>
      <div className="ml-auto flex items-center gap-0.5">
        {actions}
        {menu && <IconButton icon={Ellipsis} label={t('common.moreOptions')} size={28} onClick={menu} />}
        {onClose && <IconButton icon={X} label={t('common.close')} size={28} onClick={onClose} />}
      </div>
    </div>
  )
}

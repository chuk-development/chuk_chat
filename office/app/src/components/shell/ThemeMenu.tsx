import { Monitor, Palette, Settings } from 'lucide-react'
import type { ReactNode } from 'react'
import { useNavigate } from 'react-router'

import {
  DropdownMenu,
  DropdownMenuCheckboxItem,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuRadioGroup,
  DropdownMenuRadioItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from '@/components/ui/dropdown-menu'
import { useT } from '@/lib/i18n'
import { updateSettings, useSettings } from '@/stores/settings'
import { THEME_ORDER, THEMES, resolveTheme, type ThemeId } from '@/themes/themes'

import { IconButton } from './common'

/** Two-tone swatch: background with a foreground dot and the canvas edge. */
export function ThemeSwatch({ id, size = 16 }: { id: ThemeId; size?: number }) {
  const t = THEMES[id].tokens
  return (
    <span aria-hidden className="relative inline-flex shrink-0 overflow-hidden rounded-full border" style={{ width: size, height: size, background: t.background, borderColor: t.border }}>
      <span className="absolute inset-y-0 right-0 w-1/2" style={{ background: t.canvas }} />
      <span className="absolute rounded-full" style={{ width: size * 0.36, height: size * 0.36, left: size * 0.16, top: size * 0.32, background: t.foreground }} />
    </span>
  )
}

export function ThemeMenu({ trigger, size = 32 }: { trigger?: ReactNode; size?: number }) {
  const t = useT()
  const theme = useSettings((s) => s.theme)
  const darkPaper = useSettings((s) => s.darkPaper)
  const lang = useSettings((s) => s.language)
  const navigate = useNavigate()
  const dark = THEMES[resolveTheme(theme)].dark
  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>{trigger ?? <IconButton icon={Palette} label={t('title.theme')} size={size} data-theme-menu="" />}</DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="w-60">
        <DropdownMenuLabel className="text-xs font-normal text-muted-foreground">{t('settings.theme')}</DropdownMenuLabel>
        <DropdownMenuRadioGroup value={theme} onValueChange={(v) => updateSettings({ theme: v as ThemeId | 'system' })}>
          <DropdownMenuRadioItem value="system" className="gap-2.5 text-[13px]" data-theme-option="system">
            <Monitor className="size-4" strokeWidth={1.75} />
            {t('settings.themeSystem')}
          </DropdownMenuRadioItem>
          {THEME_ORDER.map((id) => (
            <DropdownMenuRadioItem key={id} value={id} className="gap-2.5 text-[13px]" data-theme-option={id}>
              <ThemeSwatch id={id} />
              {lang === 'en' ? THEMES[id].labelEn : THEMES[id].label}
            </DropdownMenuRadioItem>
          ))}
        </DropdownMenuRadioGroup>
        <DropdownMenuSeparator />
        <DropdownMenuCheckboxItem checked={darkPaper} disabled={!dark} onCheckedChange={(c) => updateSettings({ darkPaper: !!c })} className="text-[13px]">
          {t('settings.darkPaper')}
        </DropdownMenuCheckboxItem>
        <DropdownMenuSeparator />
        <DropdownMenuItem className="gap-2.5 text-[13px]" onSelect={() => navigate('/settings')}>
          <Settings className="size-4" strokeWidth={1.75} />
          {t('nav.settings')} …
        </DropdownMenuItem>
      </DropdownMenuContent>
    </DropdownMenu>
  )
}

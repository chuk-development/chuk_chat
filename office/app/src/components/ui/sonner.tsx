import { Toaster as Sonner, type ToasterProps } from 'sonner'

import { useSettings } from '@/stores/settings'
import { THEMES, resolveTheme } from '@/themes/themes'

/** sonner with the shadcn tokens of the active theme. */
export function Toaster(props: ToasterProps) {
  const setting = useSettings((s) => s.theme)
  const dark = THEMES[resolveTheme(setting)].dark
  return (
    <Sonner
      theme={dark ? 'dark' : 'light'}
      position="bottom-center"
      offset={44}
      toastOptions={{ className: 'text-[13px]' }}
      style={
        {
          '--normal-bg': 'var(--popover)',
          '--normal-text': 'var(--popover-foreground)',
          '--normal-border': 'var(--border)',
          '--border-radius': '8px',
        } as React.CSSProperties
      }
      {...props}
    />
  )
}

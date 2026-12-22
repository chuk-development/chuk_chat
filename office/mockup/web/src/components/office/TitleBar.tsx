import { Check, CloudCheck, History, Lock, MessageSquare, Moon, Redo2, Save, Search, Share2, Sun, Undo2 } from 'lucide-react'

import { Badge } from '@/components/ui/badge'
import { Button } from '@/components/ui/button'
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from '@/components/ui/dropdown-menu'
import { Kbd } from '@/components/ui/kbd'
import { APP_ORDER, APPS, type AppId, type Theme } from '@/lib/apps'
import { cn } from '@/lib/utils'

import { AiAvatar, IconButton, PersonAvatar, Tip } from './common'

interface TitleBarProps {
  app: AppId
  onAppChange: (app: AppId) => void
  theme: Theme
  onToggleTheme: () => void
  historyOpen: boolean
  onToggleHistory: () => void
  onShare: () => void
}

export function TitleBar({ app, onAppChange, theme, onToggleTheme, historyOpen, onToggleHistory, onShare }: TitleBarProps) {
  const info = APPS[app]
  const AppIcon = info.icon
  return (
    <header className="relative flex h-12 shrink-0 items-center border-b px-3">
      {/* Left */}
      <div className="flex min-w-0 items-center gap-2">
        <DropdownMenu>
          <Tip label="App wechseln">
            <DropdownMenuTrigger asChild>
              <button
                type="button"
                aria-label="App wechseln"
                data-icon-button=""
                className="inline-flex size-7 shrink-0 items-center justify-center rounded-sm bg-type text-white outline-none focus-visible:ring-2 focus-visible:ring-ring/50"
              >
                <AppIcon className="size-4" strokeWidth={2} />
              </button>
            </DropdownMenuTrigger>
          </Tip>
          <DropdownMenuContent align="start" className="w-48">
            {APP_ORDER.map((id) => {
              const a = APPS[id]
              const Icon = a.icon
              return (
                <DropdownMenuItem key={id} onSelect={() => onAppChange(id)} className="gap-2.5 text-[13px]">
                  <span className="flex size-6 items-center justify-center rounded-sm text-white" style={{ background: a.accent }}>
                    <Icon className="size-3.5 text-white" strokeWidth={2} />
                  </span>
                  <span className="flex-1">{a.label}</span>
                  {id === app && <Check className="size-4 text-foreground" />}
                </DropdownMenuItem>
              )
            })}
          </DropdownMenuContent>
        </DropdownMenu>

        <div className="flex items-center">
          <IconButton icon={Save} label="Speichern (Strg+S)" />
          <IconButton icon={Undo2} label="Rückgängig (Strg+Z)" />
          <IconButton icon={Redo2} label="Wiederholen (Strg+Y)" />
        </div>

        <div className="h-5 w-px bg-border" />

        <div className="flex min-w-0 items-baseline pl-1">
          <span className="truncate text-[13px] font-medium">{info.docName}</span>
          <span className="text-[13px] text-muted-foreground">{info.ext}</span>
        </div>

        <Badge variant="outline" className="h-5 gap-1 rounded-full px-2 text-[11px] font-medium text-foreground">
          <Lock className="size-3" strokeWidth={2} />
          Ende-zu-Ende
        </Badge>

        <span className="flex items-center gap-1.5 text-xs text-muted-foreground">
          <CloudCheck className="size-3.5" strokeWidth={1.75} />
          Gespeichert
        </span>
      </div>

      {/* Center */}
      <div className="absolute top-1/2 left-1/2 w-80 -translate-x-1/2 -translate-y-1/2">
        <div className="flex h-8 items-center gap-2 rounded-md border bg-background pr-1.5 pl-2.5 text-muted-foreground shadow-xs dark:bg-input/30">
          <Search className="size-4 shrink-0" strokeWidth={1.75} />
          <input
            aria-label="Suchen"
            placeholder="Suchen (Strg+F)"
            className="h-full min-w-0 flex-1 bg-transparent text-[13px] text-foreground outline-none placeholder:text-muted-foreground"
          />
          <Kbd className="h-5 border bg-muted px-1.5 font-sans text-[11px]">Strg F</Kbd>
        </div>
      </div>

      {/* Right */}
      <div className="ml-auto flex items-center gap-2">
        <div className="mr-1 flex items-center">
          <Tip label="Anna Berg">
            <span className="relative z-30 inline-flex">
              <PersonAvatar initials="AB" ring />
            </span>
          </Tip>
          <Tip label="Jonas Keller">
            <span className="relative z-20 -ml-1.5 inline-flex">
              <PersonAvatar initials="JK" ring />
            </span>
          </Tip>
          <Tip label="KI">
            <span className="relative z-10 -ml-1.5 inline-flex">
              <AiAvatar ring />
            </span>
          </Tip>
        </div>
        <div className="flex items-center gap-0.5">
          <IconButton icon={MessageSquare} label="Kommentare" size={32} />
          <IconButton icon={History} label="Versionsverlauf" size={32} active={historyOpen} onClick={onToggleHistory} />
          <IconButton
            icon={theme === 'dark' ? Sun : Moon}
            label={theme === 'dark' ? 'Helles Design' : 'Dunkles Design'}
            size={32}
            onClick={onToggleTheme}
          />
        </div>
        <Button size="sm" className={cn('h-8 gap-1.5 px-3 text-[13px]')} onClick={onShare}>
          <Share2 className="size-4" strokeWidth={1.75} />
          Teilen
        </Button>
      </div>
    </header>
  )
}

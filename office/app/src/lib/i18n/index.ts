/*
 * i18n of the shell. German is the product language and the default;
 * English is complete (a test checks every key and every ribbon label).
 *
 *   t(key, vars?)        current language, `{name}` placeholders
 *   useT()               the same as a hook (re-renders on language change)
 *   tr(text)             ribbon and command labels: German text -> current language
 *
 * Command labels in src/commands/maps.ts and the ribbon layout stay German
 * (they are the ids people see in COMMANDS.md); `ribbon.en.ts` maps each
 * German label to English.
 */
import { useCallback } from 'react'

import { settingsStore, useSettings, type Language } from '@/stores/settings'

import { de } from './de'
import { en } from './en'
import { RIBBON_EN } from './ribbon.en'

export type I18nKey = keyof typeof de
export type Vars = Record<string, string | number>

export const DICTIONARIES: Record<Language, Record<I18nKey, string>> = { de, en }

function fill(s: string, vars?: Vars): string {
  if (!vars) return s
  return s.replace(/\{(\w+)\}/g, (m, k: string) => (k in vars ? String(vars[k]) : m))
}

export function translate(lang: Language, key: I18nKey, vars?: Vars): string {
  return fill(DICTIONARIES[lang]?.[key] ?? de[key] ?? key, vars)
}

export function lang(): Language {
  return settingsStore.get().language
}

export function t(key: I18nKey, vars?: Vars): string {
  return translate(lang(), key, vars)
}

export type TFn = (key: I18nKey, vars?: Vars) => string

/** Stable per language (a new function per render made every callback that uses it change each render). */
export function useT(): TFn {
  const l = useSettings((s) => s.language)
  return useCallback((key: I18nKey, vars?: Vars) => translate(l, key, vars), [l])
}

export function useLang(): Language {
  return useSettings((s) => s.language)
}

/**
 * Ribbon text on one line: a syllable break goes ("Seiten-\nränder" ->
 * "Seitenränder"), a hyphen before a capital stays ("KI-\nAssistent" ->
 * "KI-Assistent"), a plain line break becomes a space.
 */
export function plainLabel(s: string): string {
  return s
    .replace(/-\n(?=[a-zäöüß])/g, '')
    .replace(/-\n/g, '-')
    .replace(/\n/g, ' ')
    .trim()
}

/**
 * Ribbon, command, tab and group labels: German text in, current language
 * out. Line breaks of large ribbon buttons are kept in German and dropped
 * in English (the English words wrap by themselves).
 */
export function trLabel(text: string, l: Language = lang()): string {
  if (l === 'de') return text
  return RIBBON_EN[plainLabel(text)] ?? plainLabel(text)
}

export function useTr(): (text: string) => string {
  const l = useSettings((s) => s.language)
  return useCallback((text: string) => trLabel(text, l), [l])
}

export function locale(l: Language = lang()): string {
  return l === 'de' ? 'de-DE' : 'en-GB'
}

/** "vor 5 Minuten", "gestern, 14:12", "12. Dez." */
export function formatRelative(ms: number, l: Language = lang(), now = Date.now()): string {
  const loc = locale(l)
  const diff = now - ms
  const min = Math.round(diff / 60000)
  if (min < 1) return translate(l, 'time.justNow')
  if (min < 60) return new Intl.RelativeTimeFormat(loc, { numeric: 'auto' }).format(-min, 'minute')
  const d = new Date(ms)
  const today = new Date(now)
  const time = d.toLocaleTimeString(loc, { hour: '2-digit', minute: '2-digit' })
  if (d.toDateString() === today.toDateString()) return translate(l, 'time.todayAt', { time })
  const y = new Date(now - 86400000)
  if (d.toDateString() === y.toDateString()) return translate(l, 'time.yesterdayAt', { time })
  const sameYear = d.getFullYear() === today.getFullYear()
  return d.toLocaleDateString(loc, sameYear ? { day: 'numeric', month: 'short' } : { day: 'numeric', month: 'short', year: 'numeric' })
}

export function formatDateTime(ms: number, l: Language = lang()): string {
  return new Date(ms).toLocaleString(locale(l), { dateStyle: 'short', timeStyle: 'short' })
}

export function formatDate(ms: number, l: Language = lang(), style: 'short' | 'medium' | 'long' = 'medium'): string {
  return new Date(ms).toLocaleDateString(locale(l), { dateStyle: style })
}

export function formatTime(ms: number, l: Language = lang()): string {
  return new Date(ms).toLocaleTimeString(locale(l), { hour: '2-digit', minute: '2-digit' })
}

export function formatNumber(n: number, l: Language = lang()): string {
  return n.toLocaleString(locale(l))
}

/** 1536 -> "1,5 KB" */
export function formatBytes(n: number, l: Language = lang()): string {
  const units = ['B', 'KB', 'MB', 'GB', 'TB']
  let i = 0
  let v = n
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024
    i++
  }
  return `${v.toLocaleString(locale(l), { maximumFractionDigits: v < 10 && i > 0 ? 1 : 0 })} ${units[i]}`
}

/** "Heute", "Gestern", "Montag, 21. Dezember" */
export function dayLabel(ms: number, l: Language = lang(), now = Date.now()): string {
  const d = new Date(ms)
  if (d.toDateString() === new Date(now).toDateString()) return translate(l, 'time.today')
  if (d.toDateString() === new Date(now - 86400000).toDateString()) return translate(l, 'time.yesterday')
  return d.toLocaleDateString(locale(l), { weekday: 'long', day: 'numeric', month: 'long' })
}

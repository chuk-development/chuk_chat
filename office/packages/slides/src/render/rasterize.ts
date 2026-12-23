import geistLatin from '@fontsource-variable/geist/files/geist-latin-wght-normal.woff2?url'
import geistLatinExt from '@fontsource-variable/geist/files/geist-latin-ext-wght-normal.woff2?url'
import quillCss from 'quill/dist/quill.core.css?inline'
import { createElement } from 'react'
import { flushSync } from 'react-dom'
import { createRoot } from 'react-dom/client'

import type { DeckSnapshot, SlideElement, Theme } from '../model/schema'
import slidesCss from '../styles.css?inline'
import { SlideView } from './SlideView'

/*
 * Browser-only: draw a slide to PNG. The slide is rendered off screen with
 * the same SlideView, so autofit and layout are measured by the browser,
 * then serialised into an SVG <foreignObject> (fonts and CSS inlined) and
 * painted onto a canvas.
 */

let fontCss: Promise<string> | undefined

async function toDataUrl(url: string): Promise<string> {
  const blob = await (await fetch(url)).blob()
  return new Promise((resolve, reject) => {
    const r = new FileReader()
    r.onload = () => resolve(String(r.result))
    r.onerror = () => reject(r.error)
    r.readAsDataURL(blob)
  })
}

function embeddedFonts(): Promise<string> {
  fontCss ??= Promise.all([toDataUrl(geistLatin), toDataUrl(geistLatinExt)]).then(
    ([latin, ext]) =>
      `@font-face{font-family:'Geist Variable';font-style:normal;font-weight:100 900;src:url(${latin}) format('woff2');unicode-range:U+0000-00FF,U+0131,U+0152-0153,U+02BB-02BC,U+02C6,U+02DA,U+02DC,U+0304,U+0308,U+0329,U+2000-206F,U+20AC,U+2122,U+2191,U+2193,U+2212,U+2215,U+FEFF,U+FFFD}` +
      `@font-face{font-family:'Geist Variable';font-style:normal;font-weight:100 900;src:url(${ext}) format('woff2');unicode-range:U+0100-02BA,U+02BD-02C5,U+02C7-02CC,U+02CE-02D7,U+02DD-02FF,U+0304,U+0308,U+0329,U+1D00-1DBF,U+1E00-1E9F,U+1EF2-1EFF,U+2020,U+20A0-20AB,U+20AD-20C0,U+2113,U+2C60-2C7F,U+A720-A7FF}`,
  )
  return fontCss
}

function nextFrame() {
  return new Promise<void>((r) => requestAnimationFrame(() => r()))
}

async function waitImages(root: HTMLElement) {
  await Promise.all(
    [...root.querySelectorAll('img')].map((img) => (img.complete ? Promise.resolve() : img.decode().catch(() => undefined))),
  )
}

/** Render a slide off screen and call fn with its DOM; cleans up after. */
export async function withRenderedSlide<T>(deck: DeckSnapshot, slideId: string, fn: (el: HTMLElement) => T | Promise<T>): Promise<T> {
  const slide = deck.slides.find((s) => s.id === slideId)
  if (!slide) throw new Error(`Folie ${slideId} gibt es nicht`)
  const host = document.createElement('div')
  host.style.cssText = 'position:fixed;left:-20000px;top:0;pointer-events:none;'
  document.body.appendChild(host)
  const root = createRoot(host)
  try {
    flushSync(() => root.render(createElement(SlideView, { slide, size: deck.size, theme: deck.theme, width: deck.size.w, mode: 'export' })))
    await document.fonts?.ready
    await waitImages(host)
    await nextFrame()
    return await fn(host.firstElementChild as HTMLElement)
  } finally {
    root.unmount()
    host.remove()
  }
}

/** PNG data URL of a slide. scale 2 = 1920 px wide for 16:9. */
export async function renderSlidePng(deck: DeckSnapshot, slideId: string, opts: { scale?: number; type?: 'image/png' | 'image/jpeg'; quality?: number } = {}): Promise<string> {
  const scale = opts.scale ?? 2
  const fonts = await embeddedFonts()
  const markup = await withRenderedSlide(deck, slideId, (el) => new XMLSerializer().serializeToString(el))
  const { w, h } = deck.size
  const svg =
    `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">` +
    `<foreignObject x="0" y="0" width="${w}" height="${h}">` +
    `<div xmlns="http://www.w3.org/1999/xhtml" style="width:${w}px;height:${h}px;font-family:'Geist Variable',sans-serif;">` +
    `<style>${escapeCss(fonts + quillCss + slidesCss)}</style>${markup}</div></foreignObject></svg>`
  const img = new Image()
  img.decoding = 'sync'
  const loaded = new Promise<void>((resolve, reject) => {
    img.onload = () => resolve()
    img.onerror = () => reject(new Error('Folie konnte nicht gerendert werden'))
  })
  img.src = `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`
  await loaded
  // Chrome needs a moment until fonts inside the SVG image are ready.
  await nextFrame()
  const canvas = document.createElement('canvas')
  canvas.width = Math.round(w * scale)
  canvas.height = Math.round(h * scale)
  const ctx = canvas.getContext('2d')!
  ctx.fillStyle = '#ffffff'
  ctx.fillRect(0, 0, canvas.width, canvas.height)
  ctx.drawImage(img, 0, 0, canvas.width, canvas.height)
  return canvas.toDataURL(opts.type ?? 'image/png', opts.quality ?? 0.92)
}

function escapeCss(css: string): string {
  return css.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
}

/** Exact text height of an element (pt), measured in the DOM. Used by slide_check. */
export function measureTextDom(el: SlideElement, theme: Theme): number {
  const deck: DeckSnapshot = {
    size: { w: Math.max(el.w + 20, 100), h: 4000, ratio: '16:9' },
    theme,
    slides: [{ id: 'm', index: 0, layout: 'leer', hidden: false, notes: '', elements: [{ ...el, x: 0, y: 0, rot: 0, h: 3000, autofit: 'none', valign: 'top' }] }],
  }
  const host = document.createElement('div')
  host.style.cssText = 'position:fixed;left:-20000px;top:0;pointer-events:none;'
  document.body.appendChild(host)
  const root = createRoot(host)
  try {
    flushSync(() => root.render(createElement(SlideView, { slide: deck.slides[0], size: deck.size, theme, width: deck.size.w, mode: 'export' })))
    const fit = host.querySelector('.os-fit') as HTMLElement | null
    const pad = el.padding ?? 6
    return fit ? fit.scrollHeight + pad * 2 : 0
  } finally {
    root.unmount()
    host.remove()
  }
}

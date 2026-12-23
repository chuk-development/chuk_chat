/*
 * One slide drawn read-only by the Slides package renderer (compare view).
 * Kept here because only src/integration/ imports '@office/*'.
 */
import { SlideView, type DeckSize, type SlideSnapshot, type Theme } from '@office/slides'

export function SlideThumb({ slide, size, theme, width }: { slide: SlideSnapshot; size: DeckSize; theme: Theme; width: number }) {
  return <SlideView slide={slide} size={size} theme={theme} width={width} mode="thumb" />
}

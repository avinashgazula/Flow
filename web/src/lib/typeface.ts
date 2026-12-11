import type { FontChoice, TitleFontChoice } from './store/settings'

/* Marquee uses Inter Variable across the interface and titles, with Ioskeley Mono reserved for codes. Kept for legacy
   setup/backup/sync decoding compatibility. */
export const typefaceIds: readonly FontChoice[] = ['inter']

/** Legacy saved font values all normalize to Inter. */
export function resolveTypeface(_saved: unknown): FontChoice {
  return 'inter'
}

/** Legacy saved title font values all normalize to matching the body typeface. */
export function resolveTitleFace(_saved: unknown): TitleFontChoice {
  return 'text'
}

/** No-op: Inter is applied directly via :root in styles/tokens.css. */
export function watchTypeface() {}
